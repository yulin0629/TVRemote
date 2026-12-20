import SwiftUI

// A Watch message can launch the phone without ever presenting a window.
@MainActor
final class PhoneDelegate: NSObject, UIApplicationDelegate {
    let remote = Remote()
    lazy var bridge = PhoneWatchBridge(remote: remote)

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        bridge.start()
        return true
    }
}

@main
struct TVRemoteApp: App {
    @Environment(\.scenePhase) private var phase
    @UIApplicationDelegateAdaptor(PhoneDelegate.self) private var phone
    private var remote: Remote { phone.remote }

    var body: some Scene {
        WindowGroup {
            RemoteView(remote: remote)
                .onChange(of: phone.bridge.snapshot(), initial: true) { _, _ in phone.bridge.publishSnapshot() }
        }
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
    @State private var volumeHelp = false
    @State private var quickHelp = false
    @State private var watchHelp = false
    @State private var watchTarget: UUID?
    @AppStorage("offeredWatchAccess") private var offeredWatchAccess = false
    @State private var youtubeHelp = false
    @AppStorage("inlineYouTube") private var youtubeInline = false
    @Environment(\.colorScheme) private var scheme

    private var ink: Color { scheme == .dark ? .white : Color(red: 0.15, green: 0.19, blue: 0.22) }
    private var face: Color {
        scheme == .dark ? Color(red: 0.16, green: 0.17, blue: 0.19) : Color(red: 1, green: 0.997, blue: 0.978)
    }
    private var accent: Color { Color(red: 0.06, green: 0.45, blue: 0.43) }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let wide = width > height && width >= 615
            let tablet = width >= 680 && height >= 740
            let compact = height < 705 || (hasPlayer && !tablet)
            let gap: CGFloat = compact ? 12 : (tablet ? 32 : 24)
            let margin: CGFloat = tablet ? 36 : 16
            let vertical: CGFloat = compact ? 8 : (tablet ? 32 : 12)
            // Keep the slider and shortcuts in reach. Give the pad the remaining
            // height after the header, action row, volume panel and shortcuts.
            let playerHeight: CGFloat = hasPlayer ? (remote.playback.position == nil ? 70 : 106) : 0
            let reserved = 52 + 56 + 130 + 57 + gap * (hasPlayer ? 3 : 2) + playerHeight + vertical * 2
            let size = wide ? min(486, width * 0.41, max(216, height - 116)) :
                min(tablet ? 620 : 390, width * 0.84, max(190, height - reserved - (compact ? 24 : 54)))
            let padGap = wide ? (compact ? 12 : 34) :
                min(tablet ? 96 : 44, max(12, (height - reserved - size) / 2))
            ScrollView {
                VStack(spacing: padGap) {
                    header
                    if let error = remote.error ?? remote.voice.notice {
                        Text(error).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                    }
                    if remote.standby {
                        standbyPanel
                            .frame(minHeight: max(175, height - vertical * 2 - 52 - padGap - (remote.error == nil ? 0 : 85)))
                    } else if wide {
                        HStack(spacing: compact ? 20 : 36) {
                            primaryControl(size: size)
                            controls(gap: gap)
                        }
                    } else {
                        primaryControl(size: size)
                        controls(gap: gap)
                    }
                }
                .frame(maxWidth: wide ? 1080 : (tablet ? 780 : 480))
                .padding(.horizontal, margin)
                .padding(.vertical, vertical)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .center)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(LinearGradient(colors: scheme == .dark ? [Color(red: 0.095, green: 0.11, blue: 0.125), Color(white: 0.022)] :
            [Color(red: 0.92, green: 0.94, blue: 0.94), Color(red: 0.85, green: 0.89, blue: 0.89)],
            startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .foregroundStyle(ink)
        .buttonStyle(RemotePress())
        .accessibilityHidden(youtubeSheet != nil)
        .sensoryFeedback(.impact(weight: .light), trigger: feedback)
        .onChange(of: devices || keyboard || youtubeSheet != nil || report != nil) { _, visible in
            if visible { remote.stopDrift(); remote.voice.stop() }
        }
        .alert("手機無法調整音量？", isPresented: $volumeHelp) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("在 Google TV 開啟「設定 → 遙控器與配件 → 設定遙控器按鈕 → 音量控制」，選擇 Chromecast 或串流裝置本身。這也會改變實體遙控器控制的音量。部分電視與外接音響仍需用原廠遙控器。")
        }
        .task(id: watchOffer) {
            guard let target = watchOffer else { return }
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            guard !Task.isCancelled, watchOffer == target else { return }
            offerWatch()
        }
        .onChange(of: remote.watchSelection) { watchHelp = false }
        .alert("鎖定 iPhone 後仍可用手錶遙控？", isPresented: $watchHelp) {
            Button("啟用") {
                guard watchTarget == remote.watchSelection, remote.watchID == nil else { return }
                remote.toggleWatch()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("開啟手錶遙控器時，iPhone 會在背景連到這台電視。鎖定時可用的配對資料只存在這支 iPhone 的鑰匙圈。切換電視、手動中斷或在「更多」關閉就會移除。")
        }
        .alert("啟用鎖定畫面遙控？", isPresented: $quickHelp) {
            Button("啟用") { remote.toggleQuick() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("這次連線最長開放 8 小時。若系統允許，任何拿到手機的人都能在鎖定時控制這台電視的播放和音量。期間會在本機鑰匙圈另存鎖定時可讀取的配對資料。可從「更多」關閉，或切換電視結束。")
        }
        .sheet(item: $report) { ReportSheet(report: $0) }
        .sheet(isPresented: $devices) { DeviceSheet(remote: remote) }
        .sheet(isPresented: $keyboard) { KeyboardSheet(remote: remote) }
        .alert("直接顯示 YouTube 控制？", isPresented: $youtubeHelp) {
            Button("直接顯示") { youtubeInline = true }
            Button("只開啟這次設定") { youtubeSheet = remote.playback.youtube }
            Button("取消", role: .cancel) {}
        } message: {
            Text("在遙控器直接顯示字幕、倍速和待播清單時，會將電視提供的螢幕識別資訊傳給 YouTube。可隨時從「更多」關閉。")
        }
        .sheet(item: $youtubeSheet, onDismiss: {
            if !youtubeInline || !hasPlayer { remote.youtube?.close() }
        }) { lounge in
            YouTubeSheet(lounge: lounge, remote: remote) { key in
                guard remote.youtube === lounge, lounge.phase == .kids else { return }
                press(key)
            }
        }
        .onChange(of: hasPlayer) { _, playing in
            if !playing && youtubeSheet == nil { remote.playback.youtube?.close() }
        }
        .onChange(of: remote.youtube?.id) { _, _ in youtubeSheet = nil }
        .onChange(of: remote.control.keyboardRequest) { _, count in
            guard count > 0, remote.online, !devices, report == nil, youtubeSheet == nil,
                  remote.voice.state == .idle else { return }
            keyboard = true
        }
        .onChange(of: remote.control.appPackage) { _, _ in
            if remote.control.keyboardRequest == 0 { keyboard = false }
        }
        .onChange(of: remote.standby) { _, sleeping in
            if sleeping { devices = false; keyboard = false; youtubeSheet = nil }
        }
        .onChange(of: remote.state) { _, state in
            if state == .online { devices = false }
            if state != .online { keyboard = false }
            if state == .code { devices = true }
        }
    }

    private var watchOffer: UUID? {
        guard remote.hasWatch, !offeredWatchAccess, remote.online, !remote.inBackground, !remote.standby,
              remote.watchID == nil, !devices, !keyboard, report == nil, youtubeSheet == nil,
              !watchHelp, !volumeHelp, !quickHelp, !youtubeHelp else { return nil }
        return remote.watchSelection
    }

    private func offerWatch() {
        offeredWatchAccess = true
        watchTarget = remote.watchSelection
        watchHelp = true
    }

    private var standbyPanel: some View {
        VStack(spacing: 24) {
            if remote.control.canWake != false {
                Button {
                    feedback += 1
                    remote.send(.wake)
                } label: {
                    VStack(spacing: 16) {
                        Image(systemName: "power").font(.system(size: 48, weight: .medium))
                            .frame(width: 122, height: 122).background(face, in: Circle())
                            .foregroundStyle(scheme == .dark ? Color.mint : accent)
                        Text("開機").font(.title2.bold())
                    }
                }
                .accessibilityLabel("開機")
                .disabled(remote.powerBusy)
                Text(remote.isSamsung ? "需要電視支援網路開機" : "外接螢幕須支援 HDMI-CEC 才能一起開機")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Image(systemName: "tv").font(.system(size: 48)).foregroundStyle(.secondary)
                Text("無法使用網路開機").font(.title2.bold())
                Text("請用電視電源鍵開機，再點「重連」。").foregroundStyle(.secondary)
            }
            moreMenu
        }
        .multilineTextAlignment(.center)
    }

    private var statusText: String {
        guard remote.online, !remote.standby, !remote.powerBusy else { return remote.status }
        if remote.isSamsung { return remote.youtube == nil ? "已連線 · Samsung" : "已連線 · YouTube" }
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
                            Text(remote.selected.map(remote.library.name) ?? "選擇電視").font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.65)
                            Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold))
                        }
                        HStack(spacing: 5) {
                            Circle().fill(remote.standby ? Color.orange : remote.online ? .green : .secondary).frame(width: 7, height: 7)
                            Text(statusText).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }
                }
            }.accessibilityIdentifier("devices")
            Spacer(minLength: 0)
            if remote.state == .offline, let tv = remote.selected {
                Button("重連") { remote.reconnect(tv) }.font(.headline).padding(12).background(face, in: Capsule())
                    .disabled(remote.powerBusy)
            } else if remote.online && !remote.standby && remote.control.features.contains(.power) {
                key(.power, "power", "電源", color: .red).frame(height: 52).disabled(remote.powerBusy)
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

    private func controls(gap: CGFloat) -> some View {
        VStack(spacing: gap) {
            if let playing = remote.playback.playing, remote.online {
                playbackControls(playing: playing)
            }
            HStack(spacing: 0) {
                key(.back, "arrow.uturn.left", "返回").disabled(!remote.online)
                Spacer()
                key(.home, "house.fill", "首頁").disabled(!remote.online)
                Spacer()
                if remote.isSamsung, let lounge = remote.youtube {
                    // DIAL reports an open app, not a Cast player. Keep the four
                    // media keys and only join this TV's Lounge on an explicit tap.
                    Button { youtubeSheet = lounge } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.rectangle.fill").foregroundStyle(.red)
                            Text("YouTube").font(.headline)
                        }
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.horizontal, 12).frame(height: 56)
                        .background(face, in: Capsule())
                    }
                    .accessibilityLabel("YouTube 設定")
                    .accessibilityIdentifier("youtube-settings")
                    Spacer()
                } else if (!remote.online && !remote.isSamsung) || remote.control.features.contains(.ime) {
                    Button { keyboard = true } label: {
                        icon("keyboard")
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
                    VolumePanel(remote: remote, control: remote.control, accent: accent, press: press)
                        .disabled(!remote.online)
                    if remote.control.volumeUnavailable {
                        Button { volumeHelp = true } label: {
                            Label("電視未回報音量 · 查看設定", systemImage: "info.circle")
                                .font(.footnote).frame(minHeight: 36)
                        }
                        .accessibilityIdentifier("volume-help")
                    }
                }
            }
            contextActions
        }
        .frame(maxWidth: .infinity)
    }

    private var netflix: Bool { remote.online && remote.control.appPackage == "com.netflix.ninja" }
    private var canLaunch: Bool { remote.online && remote.control.features.contains(.links) }

    @ViewBuilder private var contextActions: some View {
        if let lounge = remote.playback.youtube, hasPlayer, youtubeInline {
            YouTubeActions(lounge: lounge, face: face, tint: scheme == .dark ? .mint : accent) {
                youtubeSheet = lounge
            }
            .task(id: lounge.id) { lounge.startIfNeeded() }
        } else if remote.online && remote.isSamsung {
            HStack {
                key(.rewind, "backward.fill", "倒轉")
                Spacer()
                key(.play, "play.fill", "播放")
                Spacer()
                key(.pause, "pause.fill", "暫停")
                Spacer()
                key(.fastForward, "forward.fill", "快轉")
            }
        } else if netflix && !hasPlayer {
            HStack(spacing: 12) {
                if canLaunch { shortcut("YouTube", package: "com.google.android.youtube.tv", link: "https://www.youtube.com") }
                Button(action: togglePlayback) {
                    Label("播放或暫停", systemImage: "playpause.fill")
                        .font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(scheme == .dark ? .mint : accent)
                        .frame(maxWidth: .infinity, minHeight: 57)
                        .background(accent.opacity(0.18), in: Capsule())
                }
                .accessibilityIdentifier("netflix-toggle")
            }
        } else if (!remote.online && !remote.isSamsung) || canLaunch || remote.playback.youtube != nil {
            HStack(spacing: 16) {
                if let lounge = remote.playback.youtube {
                    Button {
                        if hasPlayer && !youtubeInline { youtubeHelp = true }
                        else { youtubeSheet = lounge }
                    } label: {
                        Label("YouTube 設定", systemImage: "play.rectangle.fill")
                            .font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity, minHeight: 57)
                            .background(face, in: Capsule())
                    }.accessibilityIdentifier("youtube-settings")
                } else {
                    shortcut("YouTube", package: "com.google.android.youtube.tv", link: "https://www.youtube.com")
                }
                if !remote.online || canLaunch {
                    shortcut("NETFLIX", package: "com.netflix.ninja", link: "netflix://")
                }
            }.disabled(!remote.online)
        }
    }

    private var voiceButton: some View {
        let state = remote.voice.state
        let isListening = if case .listening = state { true } else { false }
        return Button {
            feedback += 1
            remote.toggleVoice()
        } label: {
            if state != .idle && !isListening {
                ProgressView().frame(width: 56, height: 56).background(face, in: Circle())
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
            if remote.online && !remote.standby && !hasPlayer && !remote.isSamsung {
                Section("手動控制播放") {
                    if !netflix { Button("播放或暫停", systemImage: "playpause.fill", action: togglePlayback) }
                    Button("倒轉", systemImage: "backward.fill") { press(.rewind) }
                    Button("快轉", systemImage: "forward.fill") { press(.fastForward) }
                }
            }
            if let lounge = remote.playback.youtube, youtubeInline {
                if canLaunch {
                    Button("切換到 Netflix", systemImage: "play.tv") { remote.launch("netflix://") }
                }
                Button("YouTube 設定", systemImage: "gearshape") { youtubeSheet = lounge }
            }
            if youtubeInline && !remote.isSamsung {
                Button("收起 YouTube 控制", systemImage: "rectangle.compress.vertical") {
                    youtubeInline = false
                    remote.playback.youtube?.close()
                }
            }
            if remote.watchID != nil {
                Button("關閉手錶背景遙控", systemImage: "applewatch.slash") { remote.toggleWatch() }
            } else if remote.online && UIDevice.current.userInterfaceIdiom == .phone {
                Button("手錶背景遙控", systemImage: "applewatch") { offerWatch() }
            }
            if remote.quickEnabled {
                Button("結束鎖定畫面遙控", systemImage: "lock.slash") { remote.toggleQuick() }
            } else if remote.online && !remote.standby && !remote.isSamsung {
                Button("鎖定畫面遙控", systemImage: "lock.rectangle") { quickHelp = true }
            }
            if remote.online && !remote.standby {
                if !remote.control.features.contains(.power) {
                    Text("電視未提供電源控制")
                }
                Section("需電視支援網路按鍵或 HDMI-CEC") {
                    Button("切換輸入來源", systemImage: "rectangle.portrait.and.arrow.forward") { press(.input) }
                }
            }
            Section {
                HelpLinks.support
                HelpLinks.privacy
                Button("回報問題", systemImage: "exclamationmark.bubble") { report = IssueReport(remote: remote) }
            }
        } label: {
            icon("ellipsis")
        }
        .accessibilityLabel("更多")
        .accessibilityIdentifier("more")
    }

    private func press(_ key: TVKey) {
        guard remote.online else { return }
        feedback += 1
        remote.send(key)
    }

    private func icon(_ symbol: String, color: Color? = nil, background: Color? = nil) -> some View {
        Image(systemName: symbol).font(.system(size: 21, weight: .medium))
            .foregroundStyle(color ?? ink).frame(width: 56, height: 56)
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
                Text(name).font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(name == "NETFLIX" ? .red : ink)
                if current { Circle().fill(scheme == .dark ? Color.mint : accent).frame(width: 7, height: 7) }
            }
            .frame(maxWidth: .infinity, minHeight: 57)
            .background(face, in: Capsule())
        }
        .accessibilityLabel(name)
        .accessibilityValue(current ? "目前使用中" : "")
        .disabled(current)
    }
}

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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var phase
    @State private var drag: VolumeDrag?
    @State private var axis: Axis?

    private var dark: Bool { scheme == .dark }
    private var muted: Bool { control.isMuted == true }
    private var tracking: Bool { drag != nil && axis != .vertical }
    private var tint: Color { dark ? Color(red: 0.35, green: 0.92, blue: 0.82) : accent }
    private var levelText: String {
        if muted { return "靜音" }
        if let level = control.volumeLevel, let max = control.volumeMax { return "音量 \(level)，最高 \(max)" }
        return "音量未知"
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 12) {
                Button { stopRepeating(); press(.mute) } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : control.isMuted == nil ? "speaker.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(muted ? .white : Color.primary)
                        .frame(width: 44, height: 44)
                        .background(muted ? Color(red: 0.65, green: 0.18, blue: 0.21) : .clear, in: Circle())
                        .contentShape(Circle())
                }
                .accessibilityLabel(muted ? "取消靜音" : "靜音")
                .accessibilityValue(levelText)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if !muted, let level = control.volumeLevel, let maximum = control.volumeMax {
                        if remote.isSamsung { Text("電視").font(.subheadline.weight(.medium)) }
                        Text(String(level)).font(.system(size: 25, weight: .semibold))
                        Text("/ \(String(maximum))").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    } else {
                        Text(muted ? "靜音" : remote.isSamsung ? "電視音量" : "音量").font(.headline)
                    }
                }
                .foregroundStyle(tracking ? tint : Color.primary)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                .accessibilityHidden(true)
                Spacer(minLength: 0)
                step(.quieter, "minus", "降低音量")
                step(.louder, "plus", "提高音量")
            }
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
                    } finish: { ended in
                        drag = nil
                        if !ended { stopRepeating() }
                        // A released slider may finish one fine adjustment, never a burst.
                        pending = pending.signum()
                    }
                }
            }
            .frame(height: 58)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("volume-slider")
            .accessibilityLabel("音量")
            .accessibilityValue(levelText)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: press(.louder)
                case .decrement: press(.quieter)
                @unknown default: break
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 12)
        .background(dark ? Color(red: 0.14, green: 0.15, blue: 0.17) : Color.white, in: RoundedRectangle(cornerRadius: 29))
        .overlay(RoundedRectangle(cornerRadius: 29).stroke(.primary.opacity(0.09), lineWidth: 0.7).allowsHitTesting(false))
        .onChange(of: enabled) { stopRepeating(); drag = nil }
        .onChange(of: phase) { stopRepeating(); drag = nil }
        .onChange(of: control.volumeMax) { stopRepeating(); drag = nil }
        .onDisappear { stopRepeating() }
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
            .background(Color.primary.opacity(dark ? 0.10 : 0.07), in: Circle())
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
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityRemoveTraits(.isImage)
            .accessibilityAction { press(key) }
    }

    private func track(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            (dark ? Color(red: 0.064, green: 0.071, blue: 0.084) : Color(red: 0.87, green: 0.9, blue: 0.91))
            if let level = control.volumeLevel, let maximum = control.volumeMax {
                let progress = muted ? 0 : width * CGFloat(level) / CGFloat(maximum)
                LinearGradient(colors: [dark ? Color(red: 0.10, green: 0.72, blue: 0.65) : accent.opacity(0.84), tint],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: progress)
                Canvas { context, size in
                    let divisions = min(maximum, 50)
                    for index in 1..<divisions {
                        let x = size.width * CGFloat(index) / CGFloat(divisions)
                        let major = index.isMultiple(of: 5)
                        let height: CGFloat = major ? 13 : 5
                        let ink: Color = x <= progress ? (dark ? .black : .white) : .primary
                        context.fill(Path(roundedRect: CGRect(x: x - 0.75, y: (size.height - height) / 2,
                                                              width: 1.5, height: height), cornerRadius: 1),
                                     with: .color(ink.opacity(major ? 0.46 : 0.24)))
                    }
                }
                if !muted {
                    Capsule().fill(.white).frame(width: 7, height: tracking ? 38 : 30)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        .offset(x: min(max(8, progress), max(8, width - 8)) - 3.5)
                }
            } else {
                Label("左右滑動調整音量", systemImage: "arrow.left.and.right")
                    .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
        .frame(height: tracking ? 52 : 46)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .animation(.easeOut(duration: 0.10), value: tracking)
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

    private var centerSize: CGFloat { size * 0.435 }

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: scheme == .dark ?
                [Color(red: 0.275, green: 0.29, blue: 0.31), Color(red: 0.13, green: 0.14, blue: 0.16)] :
                [.white, face], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.13), radius: 8, y: 6)
                .overlay(Circle().stroke(.white.opacity(0.24), lineWidth: 1))
            arrow(.up, "上", "chevron.up").offset(y: -size * 0.35)
            arrow(.right, "右", "chevron.right").offset(x: size * 0.35)
            arrow(.down, "下", "chevron.down").offset(y: size * 0.35)
            arrow(.left, "左", "chevron.left").offset(x: -size * 0.35)
            VStack(spacing: 4) {
                Text("OK").font(.system(size: min(42, size * 0.098), weight: .semibold, design: .rounded))
                Text("全區可滑").font(.system(size: min(18, max(12, size * 0.044)))).opacity(0.7)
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
                guard ended, enabled, phase == .active, touching, !repeating, !holding else { return }
                if let key = motion?.key {
                    if !reduceMotion { remote.coast(key, steps: motion?.coast() ?? 0, after: lastStep) }
                } else if let highlighted { press(highlighted) }
            }.accessibilityHidden(true)
        }
        .onDisappear { reset(); remote.stopDrift() }
        .onChange(of: remote.control.appPackage) { _, _ in reset() }
        .onChange(of: phase) { _, state in if state != .active { reset(); remote.stopDrift() } }
        .onChange(of: enabled) { _, value in if !value { reset() } }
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
        if began {
            reset()
            remote.stopDrift()
            motion = PadMotion(start: startLocation, size: size)
            touching = true
            highlighted = tapKey(at: startLocation)
            return
        }
        let point = CGPoint(x: min(size, max(0, locationInPad.x)), y: min(size, max(0, locationInPad.y)))
        let old = motion?.key
        guard let count = motion?.move(to: point), let key = motion?.key else { return }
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
